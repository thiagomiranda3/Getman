// Common typography and animation ownership for themed component slots.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/motion/motion_state.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

String metricText(String value, String? unit, String? delta) =>
    [if (unit != null) '$value $unit' else value, ?delta].join('  ');

class ToggleLabel extends StatelessWidget {
  const new({required this.label, required this.track, super.key});
  final String? label;
  final Widget track;
  @override
  Widget build(BuildContext context) {
    if (label == null) return track;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label!,
          style: TextStyle(
            fontSize: context.appLayout.fontSizeNormal,
            fontWeight: context.appTypography.bodyWeight,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        SizedBox(width: context.appLayout.toggleLabelGap),
        track,
      ],
    );
  }
}

// Use the log's localized directions as labels for icon-only themes.
String logKindLabel(BuildContext context, AppLogLineKind kind) =>
    switch (kind) {
      AppLogLineKind.outgoing => 'OUT',
      AppLogLineKind.incoming => 'IN',
      AppLogLineKind.open => context.l10n.logOpen,
      AppLogLineKind.close => context.l10n.logClose,
      AppLogLineKind.error => context.l10n.logError,
    };

class LogPayload extends StatelessWidget {
  const new(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => SelectableText(
    text,
    style: TextStyle(
      fontFamily: context.appTypography.codeFontFamily,
      fontSize: context.appLayout.fontSizeCode,
      color: Theme.of(context).colorScheme.onSurface,
    ),
  );
}

/// External indicators own their ticker. Pass their animation switch through
/// the same window and accessibility gates as the custom painters below.
class PendingMotion extends StatefulWidget {
  const new({required this.animate, required this.builder, super.key});
  final bool animate;
  final Widget Function(bool active) builder;

  @override
  State<PendingMotion> createState() => _PendingMotionState();
}

class _PendingMotionState extends MotionState<PendingMotion> {
  bool _active = false;
  @override
  bool get animate => widget.animate;
  @override
  void syncMotion() {
    if (_active != motionActive) setState(() => _active = motionActive);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_active);
}

/// One ticker per mounted indicator, shared across mode changes. A static
/// indicator starts without a controller. Themes retain their own painters.
abstract class PendingIndicatorState<W extends StatefulWidget>
    extends MotionState<W> {
  Duration get period;
  AnimationController? _clock;
  AnimationController? get animation => motionEnabled ? _clock : null;

  /// Dim only the decorative mark. FadeTransition changes the render layer
  /// without rebuilding the label or the rest of the pending response.
  Widget pulse({required double minimum, required Widget child}) {
    final clock = animation;
    if (clock == null) return child;
    final fade = Tween<double>(begin: 1, end: minimum);
    final ease = CurveTween(curve: Curves.easeInOut);
    return FadeTransition(
      opacity: clock.drive(
        TweenSequence<double>([
          TweenSequenceItem(tween: fade.chain(ease), weight: 1),
          TweenSequenceItem(tween: ReverseTween(fade).chain(ease), weight: 1),
        ]),
      ),
      child: child,
    );
  }

  @override
  void syncMotion() {
    if (motionEnabled) {
      _clock ??= AnimationController(vsync: this, duration: period);
    }
    if (motionActive) {
      if (!_clock!.isAnimating) _clock!.repeat();
    } else {
      _clock?.stop();
    }
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }
}
