// Common typography and animation ownership for themed component slots.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:getman/core/theme/app_theme.dart';

String metricText(String value, String? unit, String? delta) =>
    [if (unit != null) '$value $unit' else value, ?delta].join('  ');

class ToggleLabel extends StatelessWidget {
  const ToggleLabel({required this.label, required this.track, super.key});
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

class LogPayload extends StatelessWidget {
  const LogPayload(this.text, {super.key});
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

/// One ticker per mounted indicator, shared across mode changes. A static
/// indicator starts without a controller. Themes retain their own painters.
abstract class PendingIndicatorState<W extends StatefulWidget> extends State<W>
    with SingleTickerProviderStateMixin {
  bool get animate;
  Duration get period;
  AnimationController? _clock;
  AnimationController? get animation => animate ? _clock : null;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(W oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (!animate) {
      _clock?.stop();
      return;
    }
    final clock = _clock ??= AnimationController(vsync: this, duration: period);
    if (!clock.isAnimating) unawaited(clock.repeat());
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }
}
