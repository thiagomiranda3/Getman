// One row of the key/value editor. The list owns controller identity and
// ordering. Focus and reveal state stay local, while hover repaints the
// frame without rebuilding the text fields or their autocomplete overlays.
import 'dart:async';

import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/variable_highlight_controller.dart';
import 'package:getman/core/ui/widgets/variable_text_field.dart';
import 'package:getman/core/utils/layered_variable_context.dart';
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
    this.insertion = false,
    this.keyError,
    this.fieldPrefix,
    this.showSecretToggle = false,
    this.isSecret = false,
    this.onToggleSecret,
    this.variableContext,
    this.showToggleColumn = false,
    this.isRowEnabled = true,
    this.onToggleEnabled,
    this.readOnlyWhenDisabled = false,
    this.dragEnabled = false,
    this.showDuplicate = false,
    this.showDragHandle = false,
    this.onDuplicate,
  });
  final bool showToggleColumn;
  final bool isRowEnabled;
  final VoidCallback? onToggleEnabled;
  final bool readOnlyWhenDisabled;
  // Keep row actions visible when temporarily unavailable.
  final bool dragEnabled;
  final bool showDuplicate;
  final bool showDragHandle;
  final VoidCallback? onDuplicate;
  final int rowIndex;
  final bool insertion;
  final String? keyError;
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
  final FocusNode _keyFocusNode = FocusNode();
  final FocusNode _valueFocusNode = FocusNode();

  // An IME commit may land between pointer down and the button callback.
  // Keep only a revision, never a copy of a (possibly secret) field value.
  late final _presses = <int, int>{};
  int _revision = 0;
  int? _released;

  // Listener sees the release before the button handles the same event.
  // Keyboard and accessibility actions have no associated pointer.
  void _release(PointerUpEvent event) {
    _released = _presses.remove(event.pointer);
    scheduleMicrotask(() => _released = null);
  }

  bool get _currentPress => _released == null || _released == _revision;

  // A row may move to another index or wrap onto two lines on resize.
  // Only the location key changes. Keep the underlying editable and its
  // active text input connection mounted through either move.
  final GlobalKey _keyInput = GlobalKey();
  final GlobalKey _valueInput = GlobalKey();

  @override
  void dispose() {
    _keyFocusNode.dispose();
    _valueFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(KeyValueEditorRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isSecret != widget.isSecret ||
        oldWidget.isRowEnabled != widget.isRowEnabled) {
      _revision++;
    }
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
    // A history button can set the height of the InputDecorator. Give both
    // fields the same vertical slot while leaving unused horizontal space
    // available for text. Large text can still grow past the slot.
    final decoration = InputDecoration(
      isDense: true,
      contentPadding: EdgeInsets.all(layout.controlSpacing),
      suffixIconConstraints: BoxConstraints(
        minWidth: layout.controlSpacing,
        minHeight: layout.kvButtonExtent,
        maxHeight: layout.kvButtonExtent,
      ),
      suffixIcon: widget.recentValues == null ? null : const SizedBox.shrink(),
    );
    final textStyle = TextStyle(
      fontSize: context.appLayout.fontSizeNormal,
      fontWeight: context.appTypography.titleWeight,
    );

    final keyField = requestTextField(
      key: _keyInput,
      focusNode: _keyFocusNode,
      style: textStyle,
      decoration: decoration.copyWith(
        hintText: context.l10n.fieldKey,
        errorText: widget.keyError,
        errorMaxLines: 3,
      ),
      controller: widget.keyController,
      onChanged: (value) {
        _revision++;
        if (_revealed) setState(() => _revealed = false);
        widget.onKeyChanged(value);
      },
    );

    final valueField = _valueField(
      textStyle,
      decoration.copyWith(
        hintText: context.l10n.value,
        suffixIcon: _suffix(context),
      ),
    );
    final row = Row(
      crossAxisAlignment: isPhone
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        if (widget.showDragHandle) _dragHandle(context),
        if (widget.showToggleColumn)
          FocusTraversalOrder(
            order: const NumericFocusOrder(0),
            child: _enabledToggle(context),
          ),
        Expanded(child: _cell('key', keyField)),
        if (!isPhone) ...[
          SizedBox(width: layout.controlSpacing),
          Expanded(child: _cell('val', valueField)),
          SizedBox(width: layout.tabSpacing),
        ],
        ..._actions(context),
      ],
    );
    // ReorderableListView moves the keyed row when a sibling goes away.
    // Keep its fields under their own semantics parent, even while a
    // dialog obscures the sliver and suppresses its semantics updates.
    return Listener(
      onPointerDown: (event) => _presses[event.pointer] = _revision,
      onPointerUp: _release,
      onPointerCancel: (event) => _presses.remove(event.pointer),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        // On phones the buttons sit above the value. Keep Tab on the
        // key/value pair before visiting the row's action buttons.
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: _HoverFrame(
            child: isPhone
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      row,
                      SizedBox(height: layout.tabSpacing),
                      _cell('val', valueField),
                    ],
                  )
                : row,
          ),
        ),
      ),
    );
  }

  Widget _cell(String role, Widget input) {
    final location = _fieldKey(role);
    final field = FocusTraversalOrder(
      order: NumericFocusOrder(role == 'key' ? 1 : 2),
      child: location == null
          ? input
          : KeyedSubtree(key: location, child: input),
    );
    if (widget.isRowEnabled) return field;
    return Opacity(
      opacity: context.appLayout.kvDisabledRowOpacity,
      child: widget.readOnlyWhenDisabled
          ? ExcludeFocus(child: IgnorePointer(child: field))
          : field,
    );
  }

  Widget _valueField(TextStyle textStyle, InputDecoration valueDecoration) {
    final ctx = widget.variableContext;
    final valController = widget.valController;
    final hadValue = valController.text.isNotEmpty;

    void onChanged(String value) {
      _revision++;
      // Only text edits can change whether the draft is deletable. The
      // controller also notifies during build for variable highlighting.
      if (widget.insertion && hadValue != value.isNotEmpty) setState(() {});
      widget.onValChanged(value);
    }

    // Use VariableTextField when the context is non-null and the controller
    // is a VariableHighlightController. Secret rows pass a null context (the
    // env editor), so the two paths never combine.
    return (ctx == null || valController is! VariableHighlightController)
        ? requestTextField(
            key: _valueInput,
            style: textStyle,
            focusNode: _valueFocusNode,
            obscureText: widget.isSecret && !_revealed,
            decoration: valueDecoration,
            controller: valController,
            onChanged: onChanged,
          )
        : VariableTextField(
            key: _valueInput,
            variables: ctx,
            controller: valController,
            focusNode: _valueFocusNode,
            onChanged: onChanged,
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
        onPressed: () {
          if (_currentPress) setState(() => _revealed = !_revealed);
        },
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
        return PopupMenuButton<({int revision, String value})>(
          tooltip: context.l10n.recentValues,
          icon: Icon(Icons.history, size: context.appLayout.smallIconSize),
          itemBuilder: (context) {
            if (!_currentPress) return const [];
            final suggestions = widget.recentValues!(key);
            return [
              if (suggestions.isEmpty)
                PopupMenuItem(
                  enabled: false,
                  child: Text(context.l10n.noRecentValues),
                ),
              for (final suggestion in suggestions)
                PopupMenuItem(
                  value: (revision: _revision, value: suggestion),
                  child: Text(suggestion),
                ),
            ];
          },

          onSelected: (choice) {
            if (choice.revision == _revision) _useRecent(key, choice.value);
          },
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
    _revision++;
    widget.valController.value = TextEditingValue(
      text: v,
      selection: TextSelection.collapsed(offset: v.length),
    );
    widget.onValChanged(v);
  }

  Widget _enabledToggle(BuildContext context) => SizedBox(
    width: context.appLayout.kvToggleSlotWidth,
    child: widget.insertion
        ? null
        : Checkbox(
            key: _fieldKey('enabled'),
            value: widget.isRowEnabled,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: widget.onToggleEnabled == null
                ? null
                : (_) {
                    if (_currentPress) widget.onToggleEnabled!();
                  },
          ),
  );

  Widget _dragHandle(BuildContext context) {
    if (widget.insertion) {
      final layout = context.appLayout;
      return SizedBox(width: layout.kvHandleSize + layout.tabSpacing);
    }
    final theme = Theme.of(context);
    return ReorderableDragStartListener(
      index: widget.rowIndex,
      enabled: widget.dragEnabled,
      child: MouseRegion(
        cursor: widget.dragEnabled
            ? SystemMouseCursors.grab
            : SystemMouseCursors.basic,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.appLayout.tabSpacing / 2,
          ),
          child: Icon(
            Icons.drag_indicator,
            size: context.appLayout.kvHandleSize,
            color: widget.dragEnabled
                ? theme.colorScheme.onSurfaceVariant
                : theme.disabledColor,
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
    }) {
      final extent = context.isPhone
          ? context.touchTargetMin
          : context.appLayout.kvButtonExtent;
      if (widget.insertion && onPressed == null) {
        return SizedBox.square(dimension: extent);
      }
      final action = IconButton(
        icon: Icon(icon, size: context.appLayout.kvActionSize),
        color: color,
        disabledColor: Theme.of(context).disabledColor,
        onPressed: onPressed == null
            ? null
            : () {
                if (_currentPress) onPressed();
              },
        tooltip: tooltip,
      );
      return SizedBox.square(
        dimension: extent,
        child: onPressed == null
            ? action
            : context.appDecoration.wrapInteractive(child: action),
      );
    }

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
      if (widget.showDuplicate)
        button(
          Icons.content_copy,
          colors.secondary,
          widget.onDuplicate,
          tooltip: context.l10n.duplicateRow,
        ),
      button(
        Icons.delete_outline,
        colors.onSurfaceVariant,
        widget.insertion &&
                widget.keyController.text.isEmpty &&
                widget.valController.text.isEmpty
            ? null
            : widget.onDelete,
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
