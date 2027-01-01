// Selection actions for Flutter text fields and re_editor. Read the selection
// before dismissing the toolbar. Never pull content out of an obscured field.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/developer_toolbox/domain/developer_tool.dart';
import 'package:getman/features/developer_toolbox/presentation/developer_toolbox_dialog.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart';

DeveloperTool suggestedTool(String selected) {
  final text = selected.trim();
  if (text.startsWith('{') || text.startsWith('[')) return DeveloperTool.json;
  if (RegExp(
    r'^(?:Bearer\s+)?eyJ[\w-]+\.[\w-]+\.[\w-]*$',
    caseSensitive: false,
  ).hasMatch(text)) {
    return DeveloperTool.jwt;
  }
  if (RegExp(r'^-?\d{9,13}(?:\.\d+)?$|^\d{4}-\d\d-\d\d').hasMatch(text)) {
    return DeveloperTool.timestamp;
  }
  if (RegExp(r'%[\da-fA-F]{2}|://').hasMatch(text)) return DeveloperTool.url;
  return DeveloperTool.base64;
}

List<ContextMenuButtonItem> selectionTools(
  BuildContext context,
  String selected,
  TextSelectionToolbarAnchors anchors,
  VoidCallback dismiss,
) {
  if (selected.isEmpty || context.read<RunDeveloperTool?>() == null) {
    return const [];
  }
  return [
    ContextMenuButtonItem(
      label: context.l10n.developerToolbox,
      onPressed: () {
        dismiss();
        final tool = suggestedTool(selected);
        unawaited(
          DeveloperToolboxDialog.show(
            context,
            initial: tool,
            selection: selected,
            anchor: anchors.primaryAnchor,
          ),
        );
      },
    ),
  ];
}

List<ContextMenuButtonItem> textTools(
  BuildContext context,
  EditableTextState editable,
) {
  final value = editable.textEditingValue;
  if (editable.widget.obscureText ||
      !value.selection.isValid ||
      value.selection.isCollapsed) {
    return const [];
  }
  return selectionTools(
    context,
    value.selection.textInside(value.text),
    editable.contextMenuAnchors,
    editable.hideToolbar,
  );
}

Widget toolboxTextMenu(BuildContext context, EditableTextState editable) =>
    AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editable.contextMenuAnchors,
      buttonItems: [
        ...editable.contextMenuButtonItems,
        ...textTools(context, editable),
      ],
    );

class ToolboxCodeMenu implements SelectionToolbarController {
  new(this._owner, {required this.readOnly});
  // JsonCodeEditor rebuilds on selection changes. Keep the active menu
  // attached to the editor controller across those rebuilds.
  static final _menus = Expando<ContextMenuController>();
  final bool readOnly;
  final CodeLineEditingController _owner;

  @override
  void hide(BuildContext context) => _menus[_owner]?.remove();

  @override
  void show({
    required BuildContext context,
    required CodeLineEditingController controller,
    required TextSelectionToolbarAnchors anchors,
    required LayerLink layerLink,
    required ValueNotifier<bool> visibility,
    Rect? renderRect,
  }) {
    final original = controller.value;
    final text = controller.selectedText;
    late final ContextMenuController menu;
    // A detached desktop editor does not receive the usual focus callback.
    void checkOwner() {
      if (!context.mounted) menu.remove();
    }

    // Let Escape close the menu before re_editor cancels the selection.
    KeyEventResult onKey(KeyEvent event) {
      if (event is! KeyDownEvent ||
          event.logicalKey != LogicalKeyboardKey.escape ||
          !menu.isShown ||
          !context.mounted) {
        return KeyEventResult.ignored;
      }
      menu.remove();
      return KeyEventResult.handled;
    }

    final manager = FocusManager.instance;
    menu = ContextMenuController(
      onRemove: () {
        manager
          ..removeEarlyKeyEventHandler(onKey)
          ..removeListener(checkOwner);
        _menus[_owner] = null;
      },
    );

    ContextMenuButtonItem action(
      ContextMenuButtonType type,
      VoidCallback callback,
    ) => ContextMenuButtonItem(
      type: type,
      onPressed: () {
        menu.remove();
        // The menu can stay mounted from press to release while the
        // selection changes. Never redirect a clipboard gesture.
        if (type == ContextMenuButtonType.selectAll ||
            identical(controller.value, original)) {
          callback();
        }
      },
    );

    // Escape or another click can remove this menu between down and up,
    // before the overlay leaves the tree. Ignore a late release.
    ContextMenuButtonItem whileShown(ContextMenuButtonItem item) =>
        item.copyWith(
          onPressed: () {
            if (menu.isShown && context.mounted) item.onPressed?.call();
          },
        );

    final items = [
      if (text.isNotEmpty) ...[
        if (!readOnly) action(ContextMenuButtonType.cut, controller.cut),
        action(ContextMenuButtonType.copy, () => unawaited(controller.copy())),
      ],
      if (!readOnly) action(ContextMenuButtonType.paste, controller.paste),
      action(ContextMenuButtonType.selectAll, controller.selectAll),
      ...selectionTools(context, text, anchors, menu.remove),
    ];
    menu.show(
      context: context,
      // The editor otherwise unfocuses on pointer down and removes the
      // overlay before an ordinary mouse release can activate the button.
      contextMenuBuilder: (_) => TapRegion(
        onTapOutside: (_) => menu.remove(),
        child: CodeEditorTapRegion(
          child: AdaptiveTextSelectionToolbar.buttonItems(
            anchors: anchors,
            buttonItems: items.map(whileShown).toList(),
          ),
        ),
      ),
    );
    _menus[_owner] = menu;
    manager
      ..addEarlyKeyEventHandler(onKey)
      ..addListener(checkOwner);
  }
}
