// Terminal panels, verb tags, response readouts and the segmented activity
// cursor. Shared slots keep their native interaction and selection behavior.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

AppComponents matrixComponents({required bool reduceEffects}) =>
    defaultAppComponents(reduceEffects: reduceEffects).copyWith(
      surface: _surface,
      methodBadge: (context, {required method, small = false}) => _tag(
        context,
        method,
        context.appPalette.methodColor(method),
        small: small,
      ),
      statusBadge: (context, {required statusCode}) => _tag(
        context,
        '$statusCode',
        context.appPalette.statusColor(statusCode),
        solid: true,
      ),
      metric: (context, {required label, required value, unit, delta}) =>
          Text.rich(
            TextSpan(
              text: '$label ',
              children: [
                TextSpan(
                  text: metricText(value, unit, delta),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.secondary,
                    fontWeight: context.appTypography.titleWeight,
                  ),
                ),
              ],
            ),
            style: TextStyle(
              fontFamily: context.appTypography.codeFontFamily,
              fontSize: context.appLayout.fontSizeNormal,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      pendingIndicator: (context, {label}) => _Activity(
        label: label ?? context.l10n.awaitResponse,
        animate: !reduceEffects && !MediaQuery.disableAnimationsOf(context),
      ),
    );

Widget _surface(
  BuildContext context, {
  required Widget child,
  String? title,
  String? code,
  bool accent = false,
}) {
  final theme = Theme.of(context);
  final layout = context.appLayout;
  final green = theme.colorScheme.primary;
  return Container(
    clipBehavior: Clip.hardEdge,
    decoration: context.appDecoration.panelBox(
      context,
      color: theme.cardColor.withValues(alpha: .71),
      borderWidth: accent ? layout.borderThick : layout.borderThin,
    ),
    foregroundDecoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [green, Colors.transparent, Colors.transparent, green],
        stops: const [0, .006, .994, 1],
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null || code != null)
          Padding(
            padding: EdgeInsets.all(layout.tabSpacing),
            child: Text(
              '> ${[?title, ?code].join('  ')}',
              style: TextStyle(
                fontFamily: context.appTypography.codeFontFamily,
                color: green,
                fontSize: layout.fontSizeNormal,
              ),
            ),
          ),
        Expanded(child: child),
      ],
    ),
  );
}

Widget _tag(
  BuildContext context,
  String text,
  Color ink, {
  bool small = false,
  bool solid = false,
}) {
  final layout = context.appLayout;
  return Container(
    decoration: BoxDecoration(
      color: solid ? ink : ink.withValues(alpha: .09),
      border: solid
          ? null
          : Border(
              left: BorderSide(color: ink, width: layout.borderThick),
            ),
    ),
    padding: EdgeInsets.symmetric(
      horizontal: layout.badgePaddingHorizontal,
      vertical: layout.badgePaddingVertical,
    ),
    child: Text(
      text,
      style: TextStyle(
        color: solid ? context.appPalette.onColor(ink) : ink,
        fontFamily: context.appTypography.codeFontFamily,
        fontWeight: context.appTypography.displayWeight,
        fontSize: small ? layout.fontSizeSmall : layout.fontSizeNormal,
      ),
    ),
  );
}

class _Activity extends StatefulWidget {
  const new({required this.label, required this.animate});
  final String label;
  final bool animate;

  @override
  State<_Activity> createState() => _ActivityState();
}

class _ActivityState extends PendingIndicatorState<_Activity> {
  @override
  bool get animate => widget.animate;
  @override
  Duration get period => const Duration(milliseconds: 1200);

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final color = Theme.of(context).colorScheme.primary;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: Size(layout.iconSize * 4, layout.smallIconSize),
                painter: _Segments(animation, color),
              ),
            ),
            SizedBox(height: layout.controlSpacing),
            Text(
              widget.label,
              style: TextStyle(
                fontFamily: context.appTypography.codeFontFamily,
                fontSize: layout.fontSizeNormal,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Segments extends CustomPainter {
  new(this.clock, this.color) : super(repaint: clock);
  final Animation<double>? clock;
  final Color color;
  final _paint = Paint();
  late final List<Color> _levels = List.generate(
    10,
    (i) => color.withValues(alpha: 1 - i * .09),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final cursor = ((clock?.value ?? .5) * _levels.length).floor();
    final step = size.width / _levels.length;
    for (var i = 0; i < _levels.length; i++) {
      _paint.color = _levels[(cursor - i) % _levels.length];
      canvas.drawRect(
        Rect.fromLTWH(i * step, 0, step * .7, size.height),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Segments oldDelegate) =>
      color != oldDelegate.color || clock != oldDelegate.clock;
}
