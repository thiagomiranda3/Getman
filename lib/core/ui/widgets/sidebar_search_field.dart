// Shared sidebar search and reading position. Defer filtering while typing,
// but clear immediately. Session state outlives the drawer's input clients
// and scroll positions, including when a resize replaces the whole menu.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/field_hint.dart';
import 'package:getman/core/utils/debouncer.dart';

/// Lightweight reading state owned by the workspace. A closed drawer can
/// discard its controllers, focus, debounce timer and the filtered rows.
class SidebarListSession {
  TextEditingValue _input = TextEditingValue.empty;
  double _offset = 0;

  String get query => _input.text.trim();
}

/// Keep the fractional row for a fixed-height tree, or pixels for history.
class SidebarScrollController extends ScrollController {
  new(this._session) : super(keepScrollOffset: false) {
    addListener(() {
      if (hasClients && position.hasContentDimensions && !position.outOfRange) {
        _restoreRow = false;
        _session._offset = offset / rowExtent;
      }
    });
  }

  final SidebarListSession _session;
  double rowExtent = 1;
  bool _restoreRow = false;
  double get rowOffset => _session._offset;

  /// Reposition an item that moved in the next projection. Resolve pixels
  /// only when its new height and scroll bounds are known. A manual scroll
  /// in the meantime supersedes this request.
  void restoreRowOffset(double rows) {
    if (rows == rowOffset) return;
    _session._offset = rows;
    _restoreRow = true;
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _SidebarPosition(
    this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _SidebarPosition extends ScrollPositionWithSingleContext {
  new(
    this._controller, {
    required super.physics,
    required super.context,
    required super.oldPosition,
  }) : _extent = _controller.rowExtent,
       super(
         initialPixels: _controller._session._offset * _controller.rowExtent,
         keepScrollOffset: false,
       );

  final SidebarScrollController _controller;
  double _extent;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // The library may have shrunk while the drawer was closed. The initial
    // layout has no previous dimensions for Flutter's resize correction.
    // Ask TreeView to lay out the corrected rows in this same frame.
    final extent = _controller.rowExtent;
    final rows = _controller._restoreRow ? _controller.rowOffset : null;
    _controller._restoreRow = false;
    final restore = rows != null || !hasContentDimensions || extent != _extent;
    final next = restore
        ? ((rows ?? pixels / _extent) * extent).clamp(
            minScrollExtent,
            maxScrollExtent,
          )
        : pixels;
    _extent = extent;
    final moved = next != pixels;
    if (moved) correctPixels(next);
    final accepted = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    if (!outOfRange) _controller._session._offset = pixels / extent;
    return accepted && !moved;
  }
}

class SidebarSearchController extends TextEditingController {
  new(this.onQuery, {this.session})
    : _lastInput = session?.query ?? '',
      super.fromValue(session?._input) {
    addListener(_updateQuery);
  }

  final ValueChanged<String> onQuery;
  final SidebarListSession? session;
  final _debouncer = Debouncer();
  String _lastInput;

  void _updateQuery() {
    // Preserve selection changes immediately, including the last edit before
    // a resize. An IME composition belongs only to the current input client.
    session?._input = value.isComposingRangeValid
        ? value.copyWith(composing: TextRange.empty)
        : value;
    final input = text.trim();
    if (input == _lastInput) return;
    _lastInput = input;
    if (input.isEmpty) {
      _debouncer.cancel();
      onQuery(input);
    } else {
      _debouncer.run(() => onQuery(input));
    }
  }

  @override
  void dispose() {
    _debouncer.dispose();
    super.dispose();
  }
}

class SidebarSearchField extends StatelessWidget {
  const new({
    required this.controller,
    required this.fieldKey,
    required this.hint,
    this.onOpenSearch,
    this.openSearchTooltip,
    super.key,
  });

  final TextEditingController controller;
  final Key fieldKey;
  final String hint;
  final VoidCallback? onOpenSearch;
  final String? openSearchTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = context.appLayout;
    final extent = layout.controlHeight < context.touchTargetMin
        ? context.touchTargetMin
        : layout.controlHeight;
    final slot = BoxConstraints.tightFor(width: extent, height: extent);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final canClear = value.text.isNotEmpty;
        return CallbackShortcuts(
          bindings: {
            if (canClear && value.composing.isCollapsed)
              const SingleActivator(LogicalKeyboardKey.escape):
                  controller.clear,
          },
          child: Semantics(
            label: hint,
            child: TextField(
              key: fieldKey,
              selectAllOnFocus: false,
              controller: controller,
              decoration: InputDecoration(
                hint: fieldHint(
                  context,
                  hint,
                  inputStyle: TextStyle(
                    fontSize: layout.fontSizeSmall,
                    fontWeight: context.appTypography.displayWeight,
                  ),
                ),
                prefixIconConstraints: slot,
                prefixIcon: onOpenSearch == null
                    ? Icon(Icons.search, size: layout.iconSize)
                    : IconButton(
                        tooltip: openSearchTooltip,
                        onPressed: onOpenSearch,
                        padding: EdgeInsets.zero,
                        icon: Icon(Icons.manage_search, size: layout.iconSize),
                      ),
                suffixIconConstraints: slot,
                suffixIcon: canClear
                    ? IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .clearButtonTooltip,
                        padding: EdgeInsets.zero,
                        onPressed: controller.clear,
                        icon: Icon(Icons.close, size: layout.smallIconSize),
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    context.appShape.panelRadius,
                  ),
                  borderSide: BorderSide(
                    color: theme.dividerColor,
                    width: layout.borderThin,
                  ),
                ),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: layout.controlSpacing,
                  vertical: layout.inputPaddingVertical,
                ),
                isDense: true,
              ),
              style: TextStyle(
                fontSize: layout.fontSizeNormal,
                fontWeight: context.appTypography.titleWeight,
              ),
            ),
          ),
        );
      },
    );
  }
}
