// A shared hover control for the response header and cookie rows in every
// theme. Copy and confirmation share one fixed target over the row.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/copy_feedback.dart';
import 'package:getman/l10n/l10n.dart';

/// Wraps a data row (header/cookie) and reveals a copy icon on hover that
/// copies [value] — always the row's VALUE, never the label — to the
/// clipboard. Desktop-first: the affordance is hover-driven; the wrapped
/// row's own content and hit-testing are untouched.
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

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        children: [
          widget.child,
          if (_hovered)
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              // Center + a transparency Material: rows can be shorter than
              // the icon's tap target, and IconButton needs a Material
              // ancestor inside themed (non-Material) panel boxes.
              child: Center(
                child: Material(
                  type: MaterialType.transparency,
                  child: CopyFeedback(
                    source: widget.value,
                    builder: (copy, status) => IconButton(
                      key: const ValueKey('row_copy_value_button'),
                      tooltip: context.l10n.copyValue,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        status ?? Icons.copy_outlined,
                        size: layout.smallIconSize,
                      ),
                      onPressed: () =>
                          copy(widget.value, context.l10n.valueCopied),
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
