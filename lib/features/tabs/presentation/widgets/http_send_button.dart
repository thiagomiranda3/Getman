// HTTP-only action. In-flight updates switch this button without rebuilding
// the URL field, method selector, save or export controls.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:getman/core/navigation/shortcut_catalog.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/theme/responsive.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_bloc.dart';
import 'package:getman/features/tabs/presentation/bloc/tabs_event.dart';
import 'package:getman/features/tabs/presentation/widgets/request_preflight.dart';
import 'package:getman/features/tabs/presentation/widgets/smart_paste_action.dart';
import 'package:getman/l10n/l10n.dart';
import 'package:re_editor/re_editor.dart' show CodeEditor, CodeEditorTapRegion;

class HttpSendButton extends StatefulWidget {
  const new({required this.tabId, required this.isNarrow, super.key});
  final String tabId;
  final bool isNarrow;

  @override
  State<HttpSendButton> createState() => _HttpSendButtonState();
}

typedef _Action = ({
  bool sending,
  bool runningPost,
  String? execution,
  bool visible,
});

typedef _Draft = ({
  String tabId,
  String requestId,
  int revision,
  RequestClipboardEdit? clipboard,
});

class _HttpSendButtonState extends State<HttpSendButton> {
  // Replacing a button retires its pending tap. Keep its keyboard position.
  final _focusNode = FocusNode();
  final _presses = <int, _Draft>{};
  _Draft? _released;

  // The platform can refuse a paste between down and up, leaving the
  // same revision but a document the user wasn't trying to send.
  _Draft _draft(HttpRequestTabEntity tab, RequestClipboardEdit? edit) => (
    clipboard: edit,
    tabId: tab.tabId,
    requestId: tab.config.id,
    revision: tab.requestRevision,
  );

  // On mobile re_editor clears the selection as soon as a tap leaves
  // its region. Keep Send in that region and defer only this blur while
  // the editor still owns a clipboard edit. Check at down, before InkWell.
  bool get _mobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  void _press(PointerDownEvent event) {
    // Read on demand. Selecting the revision would rebuild on every key.
    // In split view the pressed pane may still be gaining focus.
    final tabs = context.read<TabsBloc>();
    final edit = pendingRequestEdit(tabs, widget.tabId);
    if (_mobile && edit == null) {
      final focus = FocusManager.instance.primaryFocus;
      final owner = focus?.context;
      if (owner != null &&
          owner.mounted &&
          owner.findAncestorWidgetOfExactType<CodeEditor>() != null) {
        focus!.unfocus();
      }
    }
    final tab = tabs.state.tabs.byId(widget.tabId);
    if (tab != null && !tab.isSending) {
      _presses[event.pointer] = _draft(tab, edit);
    }
  }

  void _release(PointerUpEvent event) {
    // Listener sees the release before InkWell invokes onPressed in the
    // same event. Keyboard and accessibility actions own their own draft.
    _released = _presses.remove(event.pointer);
    if (_released != null) scheduleMicrotask(() => _released = null);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabId = widget.tabId;
    final isNarrow = widget.isNarrow;
    final action = context.select<TabsBloc, _Action>((bloc) {
      final state = bloc.state;
      final tab = state.tabs.byId(tabId);
      return (
        sending: tab?.isSending ?? false,
        runningPost: tab?.runningPostScript ?? false,
        execution: tab?.executionId,
        // Pressing the other split pane activates it at pointer down.
        visible:
            state.activeTab?.tabId == tabId ||
            state.splitLeftId == tabId ||
            state.splitRightId == tabId,
      );
    });
    final sending = action.sending;
    final runningPost = action.runningPost;
    final layout = context.appLayout;
    final theme = Theme.of(context);
    final sendHint = shortcutHint(
      AppShortcutAction.send,
      useMeta: useMetaShortcuts,
    );
    final buttonText = theme.elevatedButtonTheme.style?.textStyle?.resolve({});
    final style = TextStyle(
      fontFamily:
          buttonText?.fontFamily ?? theme.textTheme.labelLarge?.fontFamily,
      letterSpacing:
          buttonText?.letterSpacing ??
          theme.textTheme.labelLarge?.letterSpacing,
      fontSize: layout.fontSizeTitle,
      fontWeight: context.appTypography.displayWeight,
    );
    final strings = context.l10n;
    final cancel = isNarrow ? strings.stop : strings.cancel;
    final stopLabel = runningPost ? strings.stop : cancel;
    final gap = isNarrow ? layout.tabSpacing / 2 : layout.tabSpacing;
    final inset = isNarrow ? layout.tabSpacing : layout.controlSpacing;
    // Reserve the longer translated label without mounting an invisible
    // control. A second click during a request must hit the same target.
    double widthOf(String label) => TextPainter.computeWidth(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    ).ceilToDouble();
    final labelWidth = math.max(widthOf(strings.send), widthOf(cancel));
    final button = Tooltip(
      message: runningPost
          ? strings.stopPostScript
          : sending
          ? strings.cancelRequest
          : strings.sendTooltip(sendHint),
      child: context.appDecoration.wrapInteractive(
        child: ElevatedButton(
          // InkWell handles a release with the latest onPressed. A press
          // begun on CANCEL must never land on SEND or another execution.
          // The post-response phase belongs to the same execution. Keep
          // a pending stop gesture when only the script label changes.
          key: ValueKey((tabId, sending, action.execution, action.visible)),
          focusNode: _focusNode,
          onPressed: () {
            // The bloc can advance before the next frame replaces this key.
            final bloc = context.read<TabsBloc>();
            final live = bloc.state.activeTab;
            if (live == null ||
                live.tabId != tabId ||
                live.executionId != action.execution ||
                live.isSending != sending) {
              return;
            }
            if (sending) {
              bloc.add(CancelRequest(tabId));
            } else if (_released == null ||
                _released == _draft(live, pendingRequestEdit(bloc, tabId))) {
              dispatchPreflight(context, tabId);
            }
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: sending ? theme.colorScheme.error : null,
            foregroundColor: sending ? theme.colorScheme.onError : null,
            padding: EdgeInsets.symmetric(
              horizontal: inset,
              vertical: layout.inputPaddingVertical,
            ),
            visualDensity: VisualDensity.standard,
            minimumSize: Size(
              labelWidth + layout.smallIconSize + gap + 2 * inset,
              math.max(context.touchTargetMin, layout.controlHeight),
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          // The visible action must match onPressed on the first frame.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            key: sending ? const ValueKey('cancel') : const ValueKey('send'),
            children: [
              if (sending)
                SizedBox.square(
                  dimension: layout.smallIconSize,
                  child: PendingMotion(
                    animate: true,
                    builder: (active) => active
                        ? CircularProgressIndicator(
                            strokeWidth: layout.sendSpinnerStroke,
                            color: theme.colorScheme.onError,
                            backgroundColor: Colors.transparent,
                          )
                        : Icon(Icons.stop_rounded, size: layout.smallIconSize),
                  ),
                )
              else
                Icon(Icons.send_rounded, size: layout.smallIconSize),
              SizedBox(width: gap),
              Text(sending ? stopLabel : strings.send, style: style),
            ],
          ),
        ),
      ),
    );
    // Flutter's built-in ActivateIntent repeats while a key stays down.
    // The same focus now points at CANCEL, or SEND again after a fast POST.
    // Consume only repeats here, before the default shortcuts see them.
    return Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onKeyEvent: (_, event) {
        if (event is! KeyRepeatEvent) return KeyEventResult.ignored;
        return switch (event.logicalKey) {
          LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space => KeyEventResult.handled,
          _ => KeyEventResult.ignored,
        };
      },
      child: Listener(
        onPointerDown: _press,
        onPointerUp: _release,
        onPointerCancel: (event) => _presses.remove(event.pointer),
        child: _mobile ? CodeEditorTapRegion(child: button) : button,
      ),
    );
  }
}
