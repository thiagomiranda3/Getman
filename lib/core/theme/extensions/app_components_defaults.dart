// Default component-slot implementations that reproduce the app's CURRENT
// rendering for each surface. Themes that do not override a slot inherit these
// closures, so existing themes look identical after the slot system lands.
//
// Rules:
//  • Pull all sizes/colors/weights from context.app* — never hardcode.
//  • Each private widget stays under ~40 lines.
//  • No imports from `data/`, no GetIt, no BLoC.

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/response_data_row.dart';
import 'package:getman/core/ui/widgets/rolling_log_list.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:shimmer/shimmer.dart';

/// Returns an [AppComponents] whose every slot reproduces today's rendering.
/// Call this in theme builders that have no custom overrides.
AppComponents defaultAppComponents({bool reduceEffects = false}) {
  return AppComponents(
    surface: _defaultSurface,
    methodBadge: _defaultMethodBadge,
    statusBadge: _defaultStatusBadge,
    metric: _defaultMetric,
    toggle: _defaultToggle,
    logView: _defaultLogView,
    dataRow: _defaultDataRow,
    select: _defaultSelect,
    pendingIndicator: (context, {label}) =>
        _DefaultPendingIndicator(label: label, reduceEffects: reduceEffects),
    statusBanner: _defaultStatusBanner,
  );
}

// ---------------------------------------------------------------------------
// surface
// ---------------------------------------------------------------------------

Widget _defaultSurface(
  BuildContext context, {
  required Widget child,
  String? title,
  String? code,
  bool accent = false,
}) {
  return Container(
    decoration: context.appDecoration.panelBox(context, offset: 0),
    child: child,
  );
}

// ---------------------------------------------------------------------------
// methodBadge  — mirrors MethodBadge in lib/core/ui/widgets/method_badge.dart
// ---------------------------------------------------------------------------

Widget _defaultMethodBadge(
  BuildContext context, {
  required String method,
  bool small = false,
}) {
  return _DefaultMethodBadge(method: method, small: small);
}

class _DefaultMethodBadge extends StatelessWidget {
  const new({required this.method, required this.small});
  final String method;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final color = context.appPalette.methodColor(method);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: theme.dividerColor, width: layout.borderThin),
      ),
      child: Text(
        method,
        style: TextStyle(
          color: context.appPalette.methodOn(method),
          fontWeight: context.appTypography.displayWeight,
          fontSize: small ? layout.fontSizeSmall : layout.fontSizeNormal,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Response metadata shares a tinted surface. Keep the ink contrasted with
// the underlying surface even after the highlight fades.
// ---------------------------------------------------------------------------

Widget _defaultStatusBadge(BuildContext context, {required int statusCode}) =>
    _MetadataChip(
      label: context.l10n.status,
      value: '$statusCode',
      highlight: true,
      baseColor: context.appPalette.statusAccent(statusCode),
    );

Widget _defaultMetric(
  BuildContext context, {
  required String label,
  required String value,
  String? unit,
  String? delta,
}) => _MetadataChip(
  label: label,
  value: unit == null ? value : '$value $unit',
  baseColor: Theme.of(context).colorScheme.secondary,
);

class _MetadataChip extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.baseColor,
    this.highlight = false,
  });
  final String label;
  final String value;
  final Color baseColor;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final textColor = theme.colorScheme.onSurface;
    return TweenAnimationBuilder<Color?>(
      key: ValueKey((label, value)),
      duration: const Duration(milliseconds: 600),
      tween: ColorTween(
        begin: baseColor.withValues(alpha: highlight ? .24 : .08),
        end: baseColor.withValues(alpha: highlight ? .12 : 0),
      ),
      builder: (context, animColor, child) {
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: highlight ? layout.tabSpacing : layout.tabSpacing / 2,
            vertical: layout.tabSpacing / 2,
          ),
          decoration: BoxDecoration(
            color: animColor,
            borderRadius: BorderRadius.circular(context.appShape.inputRadius),
          ),
          child: child,
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (highlight) ...[
            Icon(Icons.circle, size: layout.tabSpacing, color: baseColor),
            SizedBox(width: layout.tabSpacing),
          ],
          Text(
            '$label: ',
            style: TextStyle(
              color: highlight ? textColor : theme.colorScheme.onSurfaceVariant,
              fontSize: layout.fontSizeSmall,
              fontWeight: context.appTypography.titleWeight,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: textColor,
              fontWeight: context.appTypography.displayWeight,
              fontSize: layout.fontSizeNormal,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// toggle
// ---------------------------------------------------------------------------

Widget _defaultToggle(
  BuildContext context, {
  required bool value,
  required ValueChanged<bool> onChanged,
  String? label,
}) {
  return _DefaultToggle(value: value, onChanged: onChanged, label: label);
}

class _DefaultToggle extends StatelessWidget {
  const new({required this.value, required this.onChanged, this.label});
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null) ...[
          Text(
            label!,
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.bodyWeight,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// logView  — mirrors _FrameRow rows in realtime_panel.dart
// ---------------------------------------------------------------------------

Widget _defaultLogView(
  BuildContext context, {
  required List<AppLogLine> lines,
  String? title,
  ScrollController? controller,
}) {
  return _DefaultLogView(lines: lines, controller: controller);
}

class _DefaultLogView extends StatelessWidget {
  const new({required this.lines, this.controller});
  final List<AppLogLine> lines;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return RollingLogList(
      controller: controller,
      padding: EdgeInsets.all(layout.isCompact ? 8 : 12),
      lines: lines,
      itemBuilder: _LogLineRow.new,
    );
  }
}

class _LogLineRow extends StatelessWidget {
  const new(this.line, int _);
  final AppLogLine line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final palette = context.appPalette;

    final (icon, color) = switch (line.kind) {
      AppLogLineKind.outgoing => (
        Icons.arrow_upward,
        theme.colorScheme.secondary,
      ),
      AppLogLineKind.incoming => (
        Icons.arrow_downward,
        theme.colorScheme.onSurface,
      ),
      AppLogLineKind.open => (Icons.link, palette.statusInk.success),
      AppLogLineKind.close => (Icons.link_off, theme.colorScheme.onSurface),
      AppLogLineKind.error => (Icons.error_outline, palette.statusInk.error),
    };

    return Padding(
      padding: EdgeInsets.only(bottom: layout.tabSpacing),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: layout.tabSpacing,
        children: [
          Icon(icon, size: layout.smallIconSize, color: color),
          SizedBox(
            width: layout.logLabelWidth(
              MediaQuery.textScalerOf(context),
              letterSpacing:
                  DefaultTextStyle.of(context).style.letterSpacing ?? 0,
            ),
            child: Text(
              logKindLabel(context, line.kind),
              style: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.displayWeight,
                color: color,
              ),
            ),
          ),
          Expanded(child: LogPayload(line.text)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// dataRow — elevated names and selectable, aligned monospace values.
// ---------------------------------------------------------------------------

Widget _defaultDataRow(
  BuildContext context, {
  required String label,
  required String value,
  bool highlight = false,
}) {
  final colors = Theme.of(context).colorScheme;
  return ResponseDataRow(
    value: value,
    highlight: highlight,
    label: SelectableText(
      label,
      style: TextStyle(
        fontWeight: context.appTypography.titleWeight,
        fontSize: context.appLayout.fontSizeNormal,
        color: colors.primary,
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// select  — a PopupMenuButton reflecting spec.selectedIndex
// ---------------------------------------------------------------------------

Widget _defaultSelect(BuildContext context, AppSelectSpec spec) {
  return _DefaultSelect(spec: spec);
}

class _DefaultSelect extends StatelessWidget {
  const new({required this.spec});
  final AppSelectSpec spec;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final selected =
        spec.selectedIndex >= 0 && spec.selectedIndex < spec.items.length
        ? spec.items[spec.selectedIndex]
        : null;
    final label = selected?.label ?? spec.placeholder ?? '';

    return PopupMenuButton<int>(
      onSelected: spec.onSelected,
      itemBuilder: (context) => [
        for (var i = 0; i < spec.items.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: [
                if (spec.items[i].leading != null) ...[
                  spec.items[i].leading!,
                  const SizedBox(width: 8),
                ],
                Text(
                  spec.items[i].label,
                  style: TextStyle(
                    fontSize: layout.fontSizeNormal,
                    fontWeight: i == spec.selectedIndex
                        ? context.appTypography.titleWeight
                        : context.appTypography.bodyWeight,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: layout.fontSizeNormal,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.arrow_drop_down,
            size: layout.iconSize,
            color: theme.colorScheme.onSurface,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Pending response preview. Fractional widths fit narrow split panes.
// ---------------------------------------------------------------------------

class _DefaultPendingIndicator extends StatelessWidget {
  const new({required this.label, required this.reduceEffects});
  final String? label;
  final bool reduceEffects;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return Semantics(
      key: const ValueKey('response_pending_indicator'),
      label: label ?? context.l10n.loadingResponse,
      child: ExcludeSemantics(
        child: PendingMotion(
          animate: !reduceEffects,
          builder: (active) => active
              ? Shimmer.fromColors(
                  baseColor: ink.withValues(alpha: .08),
                  highlightColor: ink.withValues(alpha: .16),
                  child: _PendingLines(ink),
                )
              : _PendingLines(ink.withValues(alpha: .1)),
        ),
      ),
    );
  }
}

class _PendingLines extends StatelessWidget {
  const new(this.ink);
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: layout.controlSpacing),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: layout.controlSpacing,
          children: [
            for (final width in const [.32, .70, .51, .82, .62, .38])
              FractionallySizedBox(
                widthFactor: width,
                child: Container(
                  height: layout.fontSizeCode,
                  decoration: BoxDecoration(
                    color: ink,
                    borderRadius: BorderRadius.circular(
                      context.appShape.inputRadius,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// statusBanner  — mirrors _StatusBanner in realtime_panel.dart
// ---------------------------------------------------------------------------

Widget _defaultStatusBanner(
  BuildContext context, {
  required AppBannerState state,
  required String message,
}) {
  return _DefaultStatusBanner(state: state, message: message);
}

class _DefaultStatusBanner extends StatelessWidget {
  const new({required this.state, required this.message});
  final AppBannerState state;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final palette = context.appPalette;

    final color = switch (state) {
      AppBannerState.success => palette.statusSuccess,
      AppBannerState.error => palette.statusError,
      AppBannerState.warning => palette.statusWarning,
      AppBannerState.info => theme.colorScheme.secondary,
    };
    final on = palette.onColor(color);

    final icon = switch (state) {
      AppBannerState.success => Icons.link,
      AppBannerState.error => Icons.link_off,
      AppBannerState.warning => Icons.warning_amber_outlined,
      AppBannerState.info => Icons.info_outline,
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: layout.isCompact ? 4 : 8,
      ),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: theme.dividerColor, width: layout.borderThin),
        borderRadius: BorderRadius.circular(context.appShape.panelRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: on, size: layout.smallIconSize),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              message,
              style: TextStyle(
                color: on,
                fontWeight: context.appTypography.displayWeight,
                fontSize: layout.fontSizeNormal,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
