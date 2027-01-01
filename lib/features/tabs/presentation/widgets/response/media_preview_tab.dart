// TabBarView may keep the outgoing response mounted throughout its animation.
// Pass the selection through without hiding that animation or muting editors.
import 'package:getman/core/ui/material.dart';

/// Playback is visible only if both the phone RESPONSE tab (when present)
/// and the response BODY tab are selected.
class MediaPreviewTab extends StatelessWidget {
  const new({
    required this.controller,
    required this.index,
    required this.child,
    super.key,
  });

  final TabController controller;
  final int index;
  final Widget child;

  static bool selectedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Selection>()?.selected ??
      true;

  @override
  Widget build(BuildContext context) {
    final parentSelected = selectedOf(context);
    return ListenableBuilder(
      listenable: controller,
      child: child,
      builder: (_, child) => _Selection(
        selected: parentSelected && controller.index == index,
        child: child!,
      ),
    );
  }
}

class _Selection extends InheritedWidget {
  const new({required this.selected, required super.child});

  final bool selected;

  @override
  bool updateShouldNotify(_Selection oldWidget) =>
      selected != oldWidget.selected;
}
