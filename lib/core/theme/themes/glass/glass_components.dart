// Liquid Glass content slots. Solid documents keep code and data legible.
// The optical material belongs to navigation and floating overlays.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/ui/cupertino.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/hover_copy_row.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/l10n/l10n.dart';

AppComponents glassComponents({bool reduceEffects = false}) {
  return defaultAppComponents().copyWith(
    surface: _surface,
    methodBadge: (context, {required method, small = false}) => GlassLozenge(
      text: method.toUpperCase(),
      color: context.appPalette.methodColor(method),
    ),
    statusBadge: (context, {required statusCode}) => GlassLozenge(
      text: '$statusCode',
      color: context.appPalette.statusColor(statusCode),
      label: context.l10n.status,
    ),
    metric: (context, {required label, required value, unit, delta}) =>
        GlassMetric(label: label, value: metricText(value, unit, delta)),
    toggle: (context, {required value, required onChanged, label}) =>
        LiquidSwitch(
          value: value,
          onChanged: onChanged,
          label: label,
          animate: !reduceEffects,
        ),
    logView: (context, {required lines, title, controller}) =>
        GlassLog(lines: lines, controller: controller),
    dataRow: (context, {required label, required value, highlight = false}) =>
        GlassDataRow(label: label, value: value, highlight: highlight),
    pendingIndicator: (context, {label}) => GlassActivity(
      label: label ?? context.l10n.sendingDots,
      animate: !reduceEffects,
    ),
    statusBanner: (context, {required state, required message}) =>
        GlassStatusBanner(state: state, message: message),
  );
}

Widget _surface(
  BuildContext context, {
  required Widget child,
  String? title,
  String? code,
  bool accent = false,
}) {
  return GlassDocument(title: title, child: child);
}

class GlassDocument extends StatelessWidget {
  const new({required this.child, this.title, super.key});
  final Widget child;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(context.appShape.panelRadius);
    final theme = Theme.of(context);
    final panel = ClipRRect(
      borderRadius: radius,
      child: DecoratedBox(
        decoration: context.appDecoration.panelBox(
          context,
          color: theme.cardColor,
          borderRadius: radius,
        ),
        child: child,
      ),
    );
    if (title == null) return panel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.appLayout.inputPadding,
            vertical: context.appLayout.tabSpacing,
          ),
          child: Text(title!, style: theme.textTheme.titleMedium),
        ),
        Expanded(child: panel),
      ],
    );
  }
}

class GlassLozenge extends StatelessWidget {
  const new({required this.text, required this.color, this.label, super.key});
  final String text;
  final Color color;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      margin: label != null
          ? EdgeInsets.only(right: layout.isCompact ? 8 : 12)
          : EdgeInsets.zero,
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal + 4,
        vertical: label != null
            ? layout.badgePaddingVertical + 2
            : layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: isDark ? .18 : .11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            child: const SizedBox.square(dimension: 6),
          ),
          const SizedBox(width: 5),
          if (label != null)
            Text(
              '$label: ',
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.titleWeight,
              ),
            ),
          Text(
            text,
            style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.displayWeight,
            ),
          ),
        ],
      ),
    );
  }
}

class GlassMetric extends StatelessWidget {
  const new({required this.label, required this.value, super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;

    return Container(
      margin: EdgeInsets.only(right: layout.isCompact ? 8 : 12),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: TextStyle(
              fontSize: layout.fontSizeSmall,
              fontWeight: context.appTypography.titleWeight,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontFamily: context.appTypography.codeFontFamily,
              fontSize: layout.fontSizeNormal,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

// Cupertino supplies native-style drag, keyboard focus and toggle semantics.
class LiquidSwitch extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.label,
    this.animate = true,
    super.key,
  });
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? label;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final motion = animate && !MediaQuery.disableAnimationsOf(context);
    return ToggleLabel(
      label: label,
      track: CupertinoSwitch(
        // Start at the requested position immediately in reduced mode.
        key: motion ? null : ValueKey(value),
        value: value,
        onChanged: onChanged,
        inactiveTrackColor: Theme.of(context).colorScheme.onSurface
            .withValues(alpha: .21),
      ),
    );
  }
}

class GlassLog extends StatelessWidget {
  const new({required this.lines, this.controller, super.key});
  final List<AppLogLine> lines;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return ListView.builder(
      controller: controller,
      padding: EdgeInsets.all(layout.isCompact ? 8 : 12),
      itemCount: lines.length,
      itemBuilder: (context, i) => _TerminalRow(line: lines[i]),
    );
  }
}

class _TerminalRow extends StatelessWidget {
  const new({required this.line});
  final AppLogLine line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final palette = context.appPalette;

    final (label, color) = switch (line.kind) {
      AppLogLineKind.outgoing => ('OUT', theme.colorScheme.secondary),
      AppLogLineKind.incoming => ('IN', theme.colorScheme.onSurface),
      AppLogLineKind.open => (context.l10n.logOpen, palette.statusSuccess),
      AppLogLineKind.close => (
        context.l10n.logClose,
        theme.colorScheme.onSurface,
      ),
      AppLogLineKind.error => (context.l10n.logError, palette.statusError),
    };

    return Padding(
      padding: EdgeInsets.only(bottom: layout.tabSpacing),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(context.appShape.inputRadius),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.displayWeight,
                color: color,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: LogPayload(line.text)),
        ],
      ),
    );
  }
}

// Retain hover-to-copy and contextual toolbox actions on response data.

class GlassDataRow extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    this.highlight = false,
    super.key,
  });
  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return HoverCopyRow(
      value: value,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: theme.dividerColor,
              width: layout.borderThin,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              label,
              style: TextStyle(
                color: theme.primaryColor,
                fontWeight: context.appTypography.titleWeight,
                fontSize: layout.fontSizeNormal,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SelectableText(
                value,
                contextMenuBuilder: toolboxTextMenu,
                style: TextStyle(
                  fontFamily: context.appTypography.codeFontFamily,
                  fontSize: layout.fontSizeNormal,
                  fontWeight: highlight
                      ? context.appTypography.titleWeight
                      : null,
                  color: highlight
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GlassActivity extends StatelessWidget {
  const new({required this.label, this.animate = true, super.key});
  final String label;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoActivityIndicator(
              animating: animate && !MediaQuery.disableAnimationsOf(context),
              color: theme.colorScheme.onSurfaceVariant,
              radius: 12,
            ),
            SizedBox(height: context.appLayout.controlSpacing),
            Text(label, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class GlassStatusBanner extends StatelessWidget {
  const new({required this.state, required this.message, super.key});
  final AppBannerState state;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final palette = context.appPalette;
    final isDark = theme.brightness == Brightness.dark;

    final color = switch (state) {
      AppBannerState.success => palette.statusSuccess,
      AppBannerState.error => palette.statusError,
      AppBannerState.warning => palette.statusWarning,
      AppBannerState.info => theme.colorScheme.secondary,
    };

    final icon = switch (state) {
      AppBannerState.success => Icons.link,
      AppBannerState.error => Icons.link_off,
      AppBannerState.warning => Icons.warning_amber_outlined,
      AppBannerState.info => Icons.info_outline,
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 14,
        vertical: layout.isCompact ? 4 : 8,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: isDark ? .14 : .08),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: layout.smallIconSize),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              style: TextStyle(
                color: theme.colorScheme.onSurface,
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
