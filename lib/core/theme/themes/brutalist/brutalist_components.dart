// Brutalist component-slot overrides — "ink-press / risograph print shop".
// Hard borders, hard offset shadows, uppercase, mono accents. Built as
// defaultAppComponents().copyWith(...) so unlisted slots (select) inherit.
//
// Rules: no data/GetIt/BLoC imports; theme palette constants allowed
// (file is under lib/core/theme/, exempt from avoid_hardcoded_brand_colors).

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/response_data_row.dart';
import 'package:getman/core/ui/widgets/rolling_log_list.dart';
import 'package:getman/l10n/l10n.dart';

AppComponents brutalistComponents({bool reduceEffects = false}) {
  return defaultAppComponents().copyWith(
    surface: _surface,
    methodBadge: (context, {required method, small = false}) => BrutalStamp(
      text: method,
      color: context.appPalette.methodColor(method),
    ),
    statusBadge: (context, {required statusCode}) => BrutalStamp(
      text: '$statusCode',
      color: context.appPalette.statusColor(statusCode),
      label: context.l10n.status,
    ),
    metric: (context, {required label, required value, unit, delta}) =>
        BrutalTickerChip(label: label, value: metricText(value, unit, delta)),
    toggle: (context, {required value, required onChanged, label}) =>
        BrutalSwitch(
          value: value,
          onChanged: onChanged,
          label: label,
          animate: !reduceEffects,
        ),
    logView: (context, {required lines, title, controller}) =>
        BrutalFanfoldLog(lines: lines, controller: controller),
    dataRow: (context, {required label, required value, highlight = false}) =>
        BrutalPrintedRow(label: label, value: value, highlight: highlight),
    pendingIndicator: (context, {label}) => BrutalPressIndicator(
      label: label ?? context.l10n.printing,
      animate: !reduceEffects,
    ),
    statusBanner: (context, {required state, required message}) =>
        BrutalStampBanner(state: state, message: message),
  );
}

Widget _surface(
  BuildContext context, {
  required Widget child,
  String? title,
  String? code,
  bool accent = false,
}) {
  return BrutalSlab(title: title, child: child);
}

// --- surface -------------------------------------------------------------
class BrutalSlab extends StatelessWidget {
  const new({required this.child, this.title, super.key});
  final Widget child;
  final String? title;

  @override
  Widget build(BuildContext context) {
    // Container (not DecoratedBox) so the panel border insets its child by the
    // border width (BoxDecoration.padding == border.dimensions). Without that
    // inset an opaque child — e.g. the code editor's surface fill — paints over
    // the border, leaving the editor unframed while the (transparent) toolbar
    // above still shows it. Matches how the default/classic surface behaves.
    final slab = Container(
      decoration: context.appDecoration.panelBox(context, offset: 0),
      child: child,
    );
    if (title == null) return slab;
    // Stuck-on header label: an offset, hard-shadowed tag over the slab.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StuckLabel(title!),
        Expanded(child: slab),
      ],
    );
  }
}

class _StuckLabel extends StatelessWidget {
  const new(this.title);
  final String title;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: theme.primaryColor,
        border: Border.all(color: theme.dividerColor, width: layout.borderThin),
        boxShadow: [
          BoxShadow(
            color: theme.dividerColor,
            offset: Offset(layout.borderHeavy, layout.borderHeavy),
          ),
        ],
      ),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: theme.colorScheme.onPrimary,
          fontWeight: context.appTypography.displayWeight,
          fontSize: layout.fontSizeSmall,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

// --- ink stamp (method + status) ----------------------------------------
class BrutalStamp extends StatelessWidget {
  const new({required this.text, required this.color, this.label, super.key});
  final String text;
  final Color color;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final on = context.appPalette.onColor(color);
    return Container(
      margin: label != null
          ? EdgeInsets.only(right: layout.isCompact ? 8 : 12)
          : EdgeInsets.zero,
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(
          color: theme.dividerColor,
          width: layout.borderHeavy,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.dividerColor,
            offset: Offset(layout.borderHeavy, layout.borderHeavy),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null)
            Text(
              '$label: ',
              style: TextStyle(
                color: on,
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.titleWeight,
              ),
            ),
          Text(
            text.toUpperCase(),
            style: TextStyle(
              color: on,
              fontSize: layout.fontSizeNormal,
              fontWeight: context.appTypography.displayWeight,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

// --- metric (inline ticker chip, NO shadow → fits the Wrap) -------------
class BrutalTickerChip extends StatelessWidget {
  const new({required this.label, required this.value, super.key});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    return Container(
      margin: EdgeInsets.only(right: layout.isCompact ? 8 : 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border.all(color: theme.dividerColor, width: layout.borderThin),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${label.toUpperCase()}: ',
            style: TextStyle(
              fontSize: layout.fontSizeSmall,
              fontWeight: context.appTypography.titleWeight,
              color: theme.colorScheme.onSurface,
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

// --- chunky snap switch -------------------------------------------------
class BrutalSwitch extends StatelessWidget {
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
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final track = GestureDetector(
      onTap: () => onChanged(!value),
      child: Container(
        width: 56,
        height: 28,
        decoration: BoxDecoration(
          color: value ? theme.primaryColor : theme.cardColor,
          border: Border.all(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
        ),
        child: AnimatedAlign(
          duration: animate ? const Duration(milliseconds: 90) : Duration.zero,
          curve: Curves.easeOutBack,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 24,
            height: 24,
            margin: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              // Use the surface-ready purple on the idle track.
              color: value
                  ? theme.colorScheme.secondary
                  : theme.textButtonTheme.style?.foregroundColor?.resolve({}) ??
                        theme.colorScheme.secondary,
              border: Border.all(
                color: theme.dividerColor,
                width: layout.borderThin,
              ),
              boxShadow: [
                BoxShadow(
                  color: theme.dividerColor,
                  offset: const Offset(2, 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return ToggleLabel(label: label, track: track);
  }
}

// --- fanfold line-printer log -------------------------------------------
class BrutalFanfoldLog extends StatelessWidget {
  const new({required this.lines, this.controller, super.key});
  final List<AppLogLine> lines;
  final ScrollController? controller;
  @override
  Widget build(BuildContext context) {
    return RollingLogList(
      controller: controller,
      lines: lines,
      itemBuilder: _FanfoldRow.new,
    );
  }
}

class _FanfoldRow extends StatelessWidget {
  const new(this.line, this.sequence);
  final AppLogLine line;
  final int sequence;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final label = logKindLabel(context, line.kind);
    final ink = theme.colorScheme.onSurface;
    Widget mark(IconData icon) => Icon(
      icon,
      semanticLabel: label,
      color: ink,
      size: layout.smallIconSize,
    );
    Widget arrow(String symbol) => Text(
      symbol,
      semanticsLabel: label,
      style: TextStyle(
        color: ink,
        fontFamily: context.appTypography.codeFontFamily,
      ),
    );
    final glyph = switch (line.kind) {
      AppLogLineKind.outgoing => arrow('▲'),
      AppLogLineKind.incoming => arrow('▼'),
      AppLogLineKind.open => mark(Icons.add_circle_outline),
      AppLogLineKind.close => mark(Icons.cancel_outlined),
      AppLogLineKind.error => mark(Icons.close),
    };
    return ColoredBox(
      color: sequence.isEven
          ? theme.cardColor
          : theme.dividerColor.withValues(alpha: 0.08),
      // Stretch the gutter after the text sets the row height. Measuring
      // the intrinsic height first wraps every large paragraph twice.
      child: Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: layout.fanfoldGutterWidth),
              Padding(padding: layout.fanfoldMarkerPadding, child: glyph),
              Expanded(
                child: Padding(
                  padding: layout.fanfoldTextPadding,
                  child: LogPayload(line.text),
                ),
              ),
            ],
          ),
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: layout.fanfoldGutterWidth,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(
                  end: BorderSide(
                    color: theme.dividerColor,
                    width: layout.borderThin,
                  ),
                ),
              ),
              child: ExcludeSemantics(
                child: Center(
                  child: Text('•', style: TextStyle(color: theme.dividerColor)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- dataRow: printed row ----------
class BrutalPrintedRow extends StatelessWidget {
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
    return ResponseDataRow(
      value: value,
      highlight: highlight,
      divider: theme.dividerColor.withValues(alpha: .35),
      label: Container(
        padding: EdgeInsets.symmetric(
          horizontal: layout.tabSpacing,
          vertical: layout.badgePaddingVertical,
        ),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          border: Border.all(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
        ),
        child: SelectableText(
          label,
          style: TextStyle(
            color: theme.colorScheme.onPrimary,
            fontWeight: context.appTypography.titleWeight,
            fontSize: layout.fontSizeSmall,
          ),
        ),
      ),
    );
  }
}

// --- pending: hard block-shimmer ("press run") --------------------------
class BrutalPressIndicator extends StatefulWidget {
  const new({required this.label, this.animate = true, super.key});
  final String label;
  final bool animate;
  @override
  State<BrutalPressIndicator> createState() => _BrutalPressIndicatorState();
}

class _BrutalPressIndicatorState
    extends PendingIndicatorState<BrutalPressIndicator> {
  @override
  bool get animate => widget.animate;
  @override
  Duration get period => const Duration(milliseconds: 1600);
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final labelText = Text(
      widget.label,
      style: TextStyle(
        fontFamily: context.appTypography.codeFontFamily,
        fontWeight: context.appTypography.displayWeight,
        color: theme.colorScheme.onSurface,
      ),
    );
    final block = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        height: 18,
        decoration: BoxDecoration(
          color: theme.cardColor,
          border: Border.all(
            color: theme.dividerColor,
            width: layout.borderThin,
          ),
        ),
      ),
    );
    final blocks = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          labelText,
          const SizedBox(height: 12),
          pulse(
            minimum: .76,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: List.filled(6, block),
            ),
          ),
        ],
      ),
    );
    return Semantics(
      label: widget.label,
      liveRegion: true,
      child: SingleChildScrollView(child: blocks),
    );
  }
}

// --- stamped status banner ----------------------------------------------
class BrutalStampBanner extends StatelessWidget {
  const new({required this.state, required this.message, super.key});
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(
          color: theme.dividerColor,
          width: layout.borderHeavy,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.dividerColor,
            offset: Offset(layout.borderHeavy, layout.borderHeavy),
          ),
        ],
      ),
      child: Text(
        message.toUpperCase(),
        style: TextStyle(
          color: palette.onColor(color),
          fontWeight: context.appTypography.displayWeight,
          fontSize: layout.fontSizeNormal,
          letterSpacing: 1,
        ),
      ),
    );
  }
}
