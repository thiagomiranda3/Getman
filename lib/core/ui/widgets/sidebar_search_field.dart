// Shared sidebar search. Defer expensive filtering while typing, but restore
// the unfiltered view immediately when the user clears the field.
import 'package:flutter/services.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/utils/debouncer.dart';

class SidebarSearchController extends TextEditingController {
  new(this.onQuery) {
    addListener(_updateQuery);
  }

  final ValueChanged<String> onQuery;
  final _debouncer = Debouncer();
  String _lastInput = '';

  void _updateQuery() {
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
          child: TextField(
            key: fieldKey,
            selectAllOnFocus: false,
            controller: controller,
            decoration: InputDecoration(
              hintText: hint,
              hintMaxLines: 1,
              hintStyle: theme.inputDecorationTheme.hintStyle?.copyWith(
                fontSize: layout.fontSizeSmall,
                fontWeight: context.appTypography.displayWeight,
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
        );
      },
    );
  }
}
