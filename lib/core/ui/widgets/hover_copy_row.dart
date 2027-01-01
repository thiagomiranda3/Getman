// Header and cookie rows reserve a trailing slot for Copy and its feedback.
// Hover and keyboard focus reveal it without covering or moving the value.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/l10n/l10n.dart';

/// Pass a table's current copy target through themed row builders without
/// making individual themes responsible for validating a pending gesture.
class RowCopyScope extends InheritedWidget {
  const new({
    required this.source,
    required this.canCopy,
    required super.child,
    super.key,
  });

  final Object source;
  final bool Function() canCopy;

  @override
  bool updateShouldNotify(RowCopyScope oldWidget) => source != oldWidget.source;
}

/// Wraps a data row (header/cookie) and reveals a copy icon on hover that
/// copies [value] — always the row's VALUE, never the label — to the
/// clipboard. Keep the button mounted while focus travels within this row.
class HoverCopyRow extends StatefulWidget {
  const new({required this.value, required this.child, super.key});

  /// The text placed on the clipboard when the copy icon is pressed.
  final String value;

  /// The themed row rendering (any theme's bespoke row widget).
  final Widget child;

  @override
  State<HoverCopyRow> createState() => _HoverCopyRowState();
}

class _HoverCopyRowState extends State<HoverCopyRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final scope = context.dependOnInheritedWidgetOfExactType<RowCopyScope>();
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: widget.child),
          SizedBox.square(
            dimension: layout.responseRowActionExtent,
            child: Focus(
              canRequestFocus: false,
              includeSemantics: false,
              onFocusChange: (focus) => setState(() => _focused = focus),
              child: Offstage(
                offstage: !_hovered && !_focused,
                child: Material(
                  type: MaterialType.transparency,
                  child: Semantics(
                    container: true,
                    child: CopyFeedback(
                      // A filter can replace a row at the same list index.
                      key: ValueKey(scope?.source),
                      source: widget.value,
                      builder: (copy, status) => IconButton(
                        key: const ValueKey('row_copy_value_button'),
                        tooltip: context.l10n.copyValue,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          status ?? Icons.copy_outlined,
                          size: layout.smallIconSize,
                        ),
                        onPressed: () {
                          if (scope?.canCopy() ?? true) {
                            copy(widget.value, context.l10n.valueCopied);
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
