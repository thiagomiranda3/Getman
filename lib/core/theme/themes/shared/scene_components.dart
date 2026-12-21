// Shaped tags, workspace panels, collection gestures and activity painters.
// The action silhouette also follows a request into its badge and drag chip.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/theme/themes/shared/scene_art.dart';
import 'package:getman/core/theme/themes/shared/scene_background.dart';
import 'package:getman/core/theme/themes/shared/subtle_press.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

Border _relief(Color color) {
  final light = BorderSide(
    color: Color.lerp(color, const Color(0xFFFFFFFF), .78)!,
    width: 2,
  );
  final shade = BorderSide(
    color: Color.lerp(color, const Color(0xFF000000), .62)!,
    width: 2,
  );
  return Border(left: light, top: light, right: shade, bottom: shade);
}

AppDecoration sceneDecoration(
  SceneArt art, {
  required bool raised,
  required bool luminous,
  required bool reduceEffects,
}) => AppDecoration(
  useTabBarTheme: true,
  hasIllustratedBackground: true,
  wrapInteractive: ({required child, onTap, scaleDown}) => SubtlePress(
    onTap: onTap,
    scaleDown: scaleDown,
    animate: !reduceEffects,
    child: child,
  ),
  scaffoldBackground: (context, {required child}) => SceneBackground(
    art: art,
    animate:
        art.animated &&
        !reduceEffects &&
        !MediaQuery.disableAnimationsOf(context),
    child: child,
  ),
  panelBox: (context, {color, borderWidth, offset, borderRadius}) {
    final theme = Theme.of(context);
    return BoxDecoration(
      color: color ?? theme.cardColor,
      borderRadius:
          borderRadius ?? BorderRadius.circular(context.appShape.panelRadius),
      border: raised && borderRadius == null && borderWidth != 0
          ? _relief(theme.cardColor)
          : Border.all(
              color: theme.dividerColor,
              width: borderWidth ?? context.appLayout.borderThin,
            ),
      boxShadow: luminous
          ? [
              BoxShadow(
                color: theme.colorScheme.secondary.withValues(alpha: .28),
                blurRadius: 8,
              ),
            ]
          : null,
    );
  },
  tabShape: (context, {required active, required hovered, required isFirst}) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return BoxDecoration(
      color: Color.lerp(
        theme.cardColor,
        color,
        active
            ? .15
            : hovered
            ? .08
            : 0,
      ),
      border: raised
          ? _relief(theme.cardColor)
          : Border(
              top: BorderSide(
                color: active ? color : Colors.transparent,
                width: context.appLayout.borderThick,
              ),
              right: BorderSide(color: theme.dividerColor),
              left: isFirst
                  ? BorderSide(color: theme.dividerColor)
                  : BorderSide.none,
            ),
    );
  },
);

AppMotion sceneMotion(OutlinedBorder button, {required bool reduceEffects}) {
  if (reduceEffects) return const AppMotion();
  return AppMotion(
    treeDragFeedback: (context, {required child}) => Material(
      shape: button.copyWith(
        side: BorderSide(color: Theme.of(context).colorScheme.primary),
      ),
      color: Theme.of(context).cardColor,
      child: Padding(
        padding: EdgeInsets.all(context.appLayout.tabSpacing),
        child: child,
      ),
    ),
    treeDropHighlight: (context, {required child, required active}) {
      final accent = Theme.of(context).colorScheme.secondary;
      return AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        foregroundDecoration: BoxDecoration(
          color: accent.withValues(alpha: active ? .12 : 0),
          border: Border(
            left: BorderSide(
              color: active ? accent : Colors.transparent,
              width: context.appLayout.borderHeavy,
            ),
          ),
        ),
        child: child,
      );
    },
    treeExpandFlourish: (context, {required child, required expanded}) =>
        AnimatedScale(
          scale: expanded ? 1.12 : 1,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          child: child,
        ),
  );
}

AppComponents sceneComponents(
  SceneArt art,
  OutlinedBorder button, {
  required bool reduceEffects,
  required bool raised,
}) {
  Widget badge(
    BuildContext context,
    String label,
    Color color, {
    bool small = false,
    bool solid = false,
  }) {
    final layout = context.appLayout;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: layout.badgePaddingHorizontal,
        vertical: layout.badgePaddingVertical,
      ),
      decoration: ShapeDecoration(
        color: solid ? color : color.withValues(alpha: .06),
        shape: button
            .copyWith(side: solid ? BorderSide.none : BorderSide(color: color))
            .scale(.52),
      ),
      child: Text(
        label,
        style: Theme.of(context).tabBarTheme.labelStyle!.copyWith(
          color: solid ? context.appPalette.onColor(color) : color,
          fontSize: small ? layout.fontSizeSmall : layout.fontSizeNormal,
        ),
      ),
    );
  }

  return defaultAppComponents(reduceEffects: reduceEffects).copyWith(
    surface: (context, {required child, title, code, accent = false}) {
      final theme = Theme.of(context);
      final layout = context.appLayout;
      return Container(
        clipBehavior: Clip.hardEdge,
        decoration: context.appDecoration.panelBox(
          context,
          color: theme.cardColor.withValues(alpha: raised ? 1 : .84),
          borderWidth: accent ? layout.borderThick : layout.borderThin,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null || code != null)
              Container(
                color: theme.colorScheme.primary,
                padding: EdgeInsets.all(layout.tabSpacing),
                child: Text(
                  [?title, ?code].join('  '),
                  style: theme.tabBarTheme.labelStyle!.copyWith(
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
              ),
            Expanded(child: child),
          ],
        ),
      );
    },
    methodBadge: (context, {required method, small = false}) => badge(
      context,
      method,
      context.appPalette.methodColor(method),
      small: small,
    ),
    statusBadge: (context, {required statusCode}) => badge(
      context,
      '$statusCode',
      context.appPalette.statusColor(statusCode),
      solid: true,
    ),
    pendingIndicator: (context, {label}) => _Activity(
      art: art,
      label: label ?? context.l10n.awaitResponse,
      animate: !reduceEffects && !MediaQuery.disableAnimationsOf(context),
    ),
  );
}

class _Activity extends StatefulWidget {
  const new({required this.art, required this.label, required this.animate});
  final SceneArt art;
  final String label;
  final bool animate;
  @override
  State<_Activity> createState() => _ActivityState();
}

class _ActivityState extends PendingIndicatorState<_Activity> {
  @override
  bool get animate => widget.animate;
  @override
  Duration get period => const Duration(seconds: 2);
  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: Size(layout.iconSize * 5, layout.iconSize * 1.8),
                painter: _Indicator(widget.art, theme.colorScheme, animation),
              ),
            ),
            SizedBox(height: layout.controlSpacing),
            Text(
              widget.label,
              style: theme.tabBarTheme.labelStyle!.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Indicator extends CustomPainter {
  new(this.art, ColorScheme scheme, this.clock)
    : pen = SceneCanvas(scheme),
      super(repaint: clock);
  final Animation<double>? clock;
  final SceneCanvas pen;
  final SceneArt art;
  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 100);
    pen
      ..canvas = canvas
      ..width = 100
      ..seconds = (clock?.value ?? .25) * 60;
    art.pending(pen);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Indicator oldDelegate) =>
      oldDelegate.art != art ||
      oldDelegate.clock != clock ||
      oldDelegate.pen.colors != pen.colors;
}
