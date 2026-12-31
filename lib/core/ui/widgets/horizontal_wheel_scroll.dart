// Desktop horizontal lists already consume horizontal trackpad gestures and
// Shift+wheel. Offer a vertical wheel fallback through Flutter's resolver so
// a single pointer signal cannot move the same scroll position twice.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

class HorizontalWheelScroll extends StatelessWidget {
  const new({required this.controller, required this.child, super.key});

  final ScrollController controller;
  final Widget child;

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dx != 0 ||
        event.scrollDelta.dy == 0 ||
        !controller.hasClients) {
      return;
    }
    final position = controller.position;
    if (!position.hasContentDimensions ||
        !position.physics.shouldAcceptUserOffset(position)) {
      return;
    }
    final dy = event.scrollDelta.dy;
    final delta = axisDirectionIsReversed(position.axisDirection) ? -dy : dy;
    if ((delta < 0 && position.pixels <= position.minScrollExtent) ||
        (delta > 0 && position.pixels >= position.maxScrollExtent)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (controller.positions.contains(position)) {
        position.pointerScroll(delta);
      }
    });
  }

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerSignal: _onSignal, child: child);
}
