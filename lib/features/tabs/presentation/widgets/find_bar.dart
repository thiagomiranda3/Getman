// Common Find controls for re_editor and windowed response text. Keep the
// field mounted in the first row across layout changes. Only the controls
// for match navigation move to a second row on a narrow, tall surface.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/l10n/l10n.dart';

class FindBar extends StatelessWidget {
  const new({
    required this.metrics,
    required this.query,
    required this.focus,
    required this.autofocus,
    required this.onKey,
    required this.busy,
    required this.current,
    required this.total,
    required this.previous,
    required this.next,
    required this.close,
    this.windowed = false,
    super.key,
  });

  final FindBarMetrics metrics;
  final TextEditingController query;
  final FocusNode? focus;
  final bool autofocus;
  final FocusOnKeyEventCallback onKey;
  final bool busy;
  final int current;
  final int total;
  final VoidCallback previous;
  final VoidCallback next;
  final VoidCallback close;
  final bool windowed;

  Widget _status(BuildContext context) {
    final layout = context.appLayout;
    final s = context.l10n;
    if (busy) {
      return SizedBox.square(
        key: ValueKey(windowed ? 'large_find_searching' : 'find_searching'),
        dimension: layout.smallIconSize,
        child: CircularProgressIndicator(
          strokeWidth: layout.borderThin,
          semanticsLabel: s.findSearching,
        ),
      );
    }
    final at = total == 0 ? 0 : current + 1;
    final description = total == 0 ? s.noMatches : s.findPosition(at, total);
    return Tooltip(
      message: description,
      excludeFromSemantics: true,
      child: Semantics(
        label: description,
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$at/$total',
            maxLines: 1,
            style: TextStyle(fontSize: layout.fontSizeNormal),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final navigation = [
      IconButton(
        key: windowed ? const ValueKey('large_find_prev') : null,
        tooltip: s.findPrevious,
        icon: Icon(Icons.keyboard_arrow_up, size: layout.iconSize),
        onPressed: previous,
      ),
      IconButton(
        key: windowed ? const ValueKey('large_find_next') : null,
        tooltip: s.findNext,
        icon: Icon(Icons.keyboard_arrow_down, size: layout.iconSize),
        onPressed: next,
      ),
    ];
    return Container(
      height: metrics.height,
      padding: EdgeInsets.symmetric(horizontal: layout.tabSpacing),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor,
            width: layout.borderThick,
          ),
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Focus(
                    skipTraversal: true,
                    canRequestFocus: false,
                    onKeyEvent: onKey,
                    child: TextField(
                      key: windowed ? const ValueKey('large_find_field') : null,
                      controller: query,
                      focusNode: focus,
                      autofocus: autofocus,
                      selectAllOnFocus: false,
                      decoration: InputDecoration(
                        hintText: s.find,
                        isDense: true,
                        prefixIcon: metrics.showIcon
                            ? Icon(Icons.search, size: layout.iconSize)
                            : null,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: layout.inputPadding,
                          vertical: layout.inputPaddingVertical,
                        ),
                      ),
                    ),
                  ),
                ),
                if (!metrics.stacked) ...[
                  SizedBox(width: layout.tabSpacing),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: metrics.counterWidth),
                    child: _status(context),
                  ),
                  ...navigation,
                ],
                IconButton(
                  key: windowed ? const ValueKey('large_find_close') : null,
                  tooltip: s.findClose,
                  icon: Icon(Icons.close, size: layout.iconSize),
                  onPressed: close,
                ),
              ],
            ),
          ),
          if (metrics.stacked)
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _status(context),
                    ),
                  ),
                  ...navigation,
                ],
              ),
            ),
        ],
      ),
    );
  }
}
