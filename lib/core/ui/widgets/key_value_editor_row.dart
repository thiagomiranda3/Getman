// One row of the key/value editor. The list owns controller identity and
// ordering. Focus and reveal state stay local, while hover repaints the
// frame without rebuilding the text fields or their autocomplete overlays.
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_text_field.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
import 'package:getman/features/developer_toolbox/presentation/contextual_toolbox.dart';
import 'package:getman/l10n/l10n.dart';

class KeyValueEditorRow extends StatefulWidget {
  const new({
    required this.keyController,
    required this.valController,
    required this.recentValues,
    required this.supportsRecentValues,
    required this.onKeyChanged,
    required this.onValChanged,
    required this.onDelete,
    super.key,
    this.rowIndex = 0,
    this.fieldPrefix,
    this.showSecretToggle = false,
    this.isSecret = false,
    this.onToggleSecret,
    this.variableContext,
    this.showToggleColumn = false,
    this.showCheckbox = false,
    this.isRowEnabled = true,
    this.onToggleEnabled,
    this.readOnlyWhenDisabled = false,
    this.reserveDragHandle = false,
    this.reserveDuplicate = false,
    this.showDragHandle = false,
    this.onDuplicate,
  });
  final bool showToggleColumn;
  final bool showCheckbox;
  final bool isRowEnabled;
  final VoidCallback? onToggleEnabled;
  final bool readOnlyWhenDisabled;
  // Keep columns aligned when a blank or disabled row gains actions.
  final bool reserveDragHandle;
  final bool reserveDuplicate;
  final bool showDragHandle;
  final VoidCallback? onDuplicate;
  final int rowIndex;
  final String? fieldPrefix;
  final TextEditingController keyController;
  final bool Function(String key)? supportsRecentValues;
  final List<String> Function(String key)? recentValues;
  final TextEditingController valController;

  final ValueChanged<String> onKeyChanged;
  final ValueChanged<String> onValChanged;
  final VoidCallback onDelete;
  final bool showSecretToggle;
  final bool isSecret;
  final VoidCallback? onToggleSecret;
  final LayeredVariableContext? variableContext;

  @override
  State<KeyValueEditorRow> createState() => _KeyValueEditorRowState();
}

class _KeyValueEditorRowState extends State<KeyValueEditorRow> {
  bool _revealed = false;
  final FocusNode _valueFocusNode = FocusNode();

  @override
  void dispose() {
    _valueFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(KeyValueEditorRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reset reveal whenever secret status flips so a row re-marked secret
    // always starts obscured instead of inheriting a stale "revealed".
    if (oldWidget.isSecret != widget.isSecret) _revealed = false;
  }

  Key? _fieldKey(String role) => widget.fieldPrefix == null
      ? null
      : ValueKey('${widget.fieldPrefix}_${role}_${widget.rowIndex}');

  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final isPhone = context.isPhone;
    final fieldPadding = EdgeInsets.all(layout.controlSpacing);
    final textStyle = TextStyle(
      fontSize: context.appLayout.fontSizeNormal,
      fontWeight: context.appTypography.titleWeight,
    );

    final keyField = TextField(
      contextMenuBuilder: toolboxTextMenu,
      key: _fieldKey('key'),
      style: textStyle,
      decoration: InputDecoration(
        hintText: context.l10n.fieldKey,
        isDense: true,
        contentPadding: fieldPadding,
      ),
      controller: widget.keyController,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: widget.onKeyChanged,
    );

    final valueField = _valueField(context, textStyle, fieldPadding);
    final row = Row(
      crossAxisAlignment: isPhone
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        if (widget.showDragHandle)
          _dragHandle(context)
        else if (widget.reserveDragHandle)
          SizedBox(width: layout.kvHandleSize + layout.tabSpacing),
        if (widget.showToggleColumn) _enabledToggle(context),
        Expanded(child: _cell(context, keyField)),
        if (!isPhone) ...[
          SizedBox(width: layout.controlSpacing),
          Expanded(child: _cell(context, valueField)),
          SizedBox(width: layout.tabSpacing),
        ],
        ..._actions(context),
      ],
    );
    return _HoverFrame(
      child: isPhone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row,
                SizedBox(height: layout.tabSpacing),
                _cell(context, valueField),
              ],
            )
          : row,
    );
  }

  Widget _cell(BuildContext context, Widget field) {
    if (widget.isRowEnabled) return field;
    return Opacity(
      opacity: context.appLayout.kvDisabledRowOpacity,
      child: widget.readOnlyWhenDisabled
          ? ExcludeFocus(child: IgnorePointer(child: field))
          : field,
    );
  }

  Widget _valueField(
    BuildContext context,
    TextStyle textStyle,
    EdgeInsets fieldPadding,
  ) {
    // Build the value field decoration once so both the plain path and the
    // VariableTextField path share the exact same decoration.
    final valueDecoration = InputDecoration(
      hintText: context.l10n.value,
      isDense: true,
      contentPadding: fieldPadding,

      suffixIconConstraints: BoxConstraints(
        minWidth: context.appLayout.kvButtonExtent,
        minHeight: context.appLayout.kvButtonExtent,
      ),
      suffixIcon: _suffix(context),
    );
    final ctx = widget.variableContext;
    final valController = widget.valController;

    // Use VariableTextField when the context is non-null and the controller
    // is a VariableHighlightController. Secret rows pass a null context (the
    // env editor), so the two paths never combine.
    return (ctx == null || valController is! VariableHighlightController)
        ? TextField(
            contextMenuBuilder: toolboxTextMenu,
            key: _fieldKey('val'),
            style: textStyle,
            focusNode: _valueFocusNode,
            obscureText: widget.isSecret && !_revealed,
            decoration: valueDecoration,
            controller: valController,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: widget.onValChanged,
          )
        : VariableTextField(
            fieldKey: _fieldKey('val'),
            variables: ctx,
            controller: valController,
            focusNode: _valueFocusNode,
            onChanged: widget.onValChanged,
            decoration: valueDecoration,
            style: textStyle,
          );
  }

  Widget? _suffix(BuildContext context) {
    if (widget.isSecret) {
      return IconButton(
        visualDensity: VisualDensity.compact,
        icon: Icon(
          _revealed ? Icons.visibility_off : Icons.visibility,
          size: context.appLayout.kvHandleSize,
        ),
        tooltip: _revealed ? context.l10n.hideValue : context.l10n.revealValue,
        onPressed: () => setState(() => _revealed = !_revealed),
      );
    }
    if (widget.recentValues == null || !widget.isRowEnabled) return null;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.keyController,
      builder: (context, value, child) {
        final key = value.text.trim();
        if (key.isEmpty || widget.supportsRecentValues?.call(key) == false) {
          return const SizedBox.shrink();
        }
        return PopupMenuButton<String>(
          tooltip: context.l10n.recentValues,
          icon: Icon(Icons.history, size: context.appLayout.smallIconSize),
          itemBuilder: (context) {
            final suggestions = widget.recentValues!(key);
            return [
              if (suggestions.isEmpty)
                PopupMenuItem(
                  enabled: false,
                  child: Text(context.l10n.noRecentValues),
                ),
              for (final suggestion in suggestions)
                PopupMenuItem(value: suggestion, child: Text(suggestion)),
            ];
          },

          onSelected: (v) => _useRecent(key, v),
        );
      },
    );
  }

  void _useRecent(String key, String v) {
    if (!mounted ||
        widget.keyController.text.trim() != key ||
        !widget.isRowEnabled) {
      return;
    }
    widget.valController.value = TextEditingValue(
      text: v,
      selection: TextSelection.collapsed(offset: v.length),
    );
    widget.onValChanged(v);
  }

  Widget _enabledToggle(BuildContext context) => SizedBox(
    width: context.appLayout.kvToggleSlotWidth,
    child: widget.showCheckbox
        ? Checkbox(
            key: _fieldKey('enabled'),
            value: widget.isRowEnabled,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: (_) => widget.onToggleEnabled?.call(),
          )
        : null,
  );
  Widget _dragHandle(BuildContext context) {
    final theme = Theme.of(context);
    return ReorderableDragStartListener(
      index: widget.rowIndex,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.appLayout.tabSpacing / 2,
          ),
          child: Icon(
            Icons.drag_indicator,
            size: context.appLayout.kvHandleSize,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget button(
      IconData icon,
      Color color,
      VoidCallback? onPressed, {
      String? tooltip,
    }) => SizedBox.square(
      dimension: context.isPhone
          ? context.touchTargetMin
          : context.appLayout.kvButtonExtent,
      child: context.appDecoration.wrapInteractive(
        child: IconButton(
          icon: Icon(icon, size: context.appLayout.kvActionSize, color: color),
          onPressed: onPressed,
          tooltip: tooltip,
        ),
      ),
    );
    return [
      if (widget.showSecretToggle)
        button(
          widget.isSecret ? Icons.lock_outline : Icons.lock_open_outlined,
          widget.isSecret
              ? colors.secondary
              : colors.onSurface.withValues(alpha: 0.5),
          widget.onToggleSecret,
          tooltip: widget.isSecret
              ? context.l10n.unmarkSecret
              : context.l10n.markSecret,
        ),
      if (widget.onDuplicate != null)
        button(
          Icons.content_copy,
          colors.secondary,
          widget.onDuplicate,
          tooltip: context.l10n.duplicateRow,
        )
      else if (widget.reserveDuplicate)
        SizedBox(
          width: context.isPhone
              ? context.touchTargetMin
              : context.appLayout.kvButtonExtent,
        ),
      button(
        Icons.delete_outline,
        colors.onSurfaceVariant,
        widget.onDelete,
        tooltip: context.l10n.delete,
      ),
    ];
  }
}

class _HoverFrame extends StatefulWidget {
  const new({required this.child});
  final Widget child;
  @override
  State<_HoverFrame> createState() => _HoverFrameState();
}

class _HoverFrameState extends State<_HoverFrame> {
  bool _isHovered = false;
  bool _hasFocus = false;
  @override
  Widget build(BuildContext context) {
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final isPhone = context.isPhone;
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Focus(
        canRequestFocus: false,
        includeSemantics: false,
        onFocusChange: (focused) => setState(() => _hasFocus = focused),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : kThemeChangeDuration,
          curve: Curves.easeOut,
          margin: EdgeInsets.only(
            bottom: isPhone ? layout.controlSpacing : layout.tabSpacing,
          ),
          padding: layout.kvRowInsets(phone: isPhone),
          decoration: BoxDecoration(
            color: _hasFocus
                ? theme.colorScheme.primary.withValues(alpha: .06)
                : _isHovered
                ? theme.hoverColor
                : (isPhone ? theme.colorScheme.surface : Colors.transparent),
            borderRadius: BorderRadius.circular(context.appShape.panelRadius),
            border: Border.all(
              color: _hasFocus
                  ? AppPalette.focusInk(theme.colorScheme)
                        .withValues(alpha: .32)
                  : isPhone
                  ? theme.dividerColor.withValues(alpha: 0.6)
                  : (_isHovered
                        ? theme.dividerColor.withValues(alpha: 0.5)
                        : Colors.transparent),
              width: layout.borderThin,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
